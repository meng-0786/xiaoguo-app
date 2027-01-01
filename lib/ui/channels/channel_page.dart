import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../channels/channel_controller.dart';
import '../../channels/channel_image_loader.dart';
import '../../channels/channel_models.dart';
import '../../channels/channel_playback.dart';
import '../../channels/channel_store.dart';
import '../../channels/channel_tdlib.dart';
import '../../local_store.dart';
import '../app_scope.dart';
import '../player/playback_page.dart';
import '../widgets/hg_settings_ui.dart';
import '../widgets/page_header.dart';
import 'channel_manage_page.dart';

const channelActionColor = Color(0xFF304E7A);

InputDecoration channelFieldDecoration(
  BuildContext context, {
  required String hint,
  Widget? suffixIcon,
}) {
  final scheme = Theme.of(context).colorScheme;
  final p = HgPalette.of(context);
  return InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: p.dim, fontSize: 15),
    filled: true,
    fillColor: p.s2,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    suffixIcon: suffixIcon,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: .35)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: channelActionColor, width: 1.2),
    ),
  );
}

ButtonStyle channelPrimaryButtonStyle() => FilledButton.styleFrom(
  backgroundColor: channelActionColor,
  foregroundColor: Colors.white,
  minimumSize: const Size(0, 50),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
);

class ChannelPage extends StatefulWidget {
  const ChannelPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<ChannelPage> createState() => _ChannelPageState();
}

class _ChannelPageState extends State<ChannelPage> {
  ChannelController? _controller;
  final _input = TextEditingController();
  String? _bootstrapError;
  String? _subscribeError;
  bool _subscribing = false;
  bool _showBlocked = false;
  bool _loadingStore = true;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loadingStore = true;
      _bootstrapError = null;
    });
    try {
      final store = await ChannelStore.open(profileId: widget.store.profile.id);
      if (!mounted) {
        store.dispose();
        return;
      }
      final controller = ChannelController(store: store);
      controller.addListener(_changed);
      setState(() {
        _controller = controller;
        _loadingStore = false;
      });
      await controller.initialize();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _bootstrapError = '$error';
        _loadingStore = false;
      });
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_changed);
      controller.dispose();
    }
    _input.dispose();
    super.dispose();
  }

  Future<void> _subscribe() async {
    final controller = _controller;
    if (controller == null || _subscribing) return;
    final text = _input.text.trim();
    if (text.isEmpty) {
      setState(() => _subscribeError = '请输入频道用户名或链接');
      return;
    }
    setState(() {
      _subscribing = true;
      _subscribeError = null;
    });
    try {
      final added = await controller.subscribe(text);
      if (!mounted) return;
      _input.clear();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(added ? '已订阅，正在读取频道内容…' : '这个频道已订阅，正在刷新')),
      );
    } on ChannelException catch (error) {
      if (mounted) setState(() => _subscribeError = error.message);
    } catch (_) {
      if (mounted) setState(() => _subscribeError = '订阅失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  Future<void> _refresh() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.tdlib.stage == ChannelTdlibStage.error) {
      unawaited(controller.tdlib.start());
    }
    await controller.refresh();
    if (!mounted) return;
    final failed = controller.errors.isNotEmpty;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(failed ? '刷新完成，部分频道读取失败（可在列表顶部重试）' : '频道内容已刷新'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openManage() async {
    final controller = _controller;
    if (controller == null) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => ChannelManagePage(controller: controller),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAllChannels() async {
    final controller = _controller;
    if (controller == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // 用根导航器：弹层盖在 AppShell 底栏之上，且 MediaQuery 的底部
      // padding 只含系统手势区，不会把整条 Dock 高度算成弹层空白。
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final subs = controller.subscriptions;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              // 内容少时按实际高度收紧；频道多了才长高，最多到屏幕 80%
              // 后用 SingleChildScrollView 自己滚动（shrinkWrap 保住短内容）。
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .8,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '全部频道',
                                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${subs.length} 个',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('channel-filter-all'),
                          label: const Text('全部'),
                          selected: controller.selectedKey == null,
                          onSelected: (_) {
                            controller.selectChannel(null);
                            Navigator.pop(sheetContext);
                          },
                        ),
                        for (final sub in subs)
                          ChoiceChip(
                            key: ValueKey('channel-filter-${sub.key}'),
                            label: Text(
                              sub.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: controller.selectedKey == sub.key,
                            onSelected: (_) {
                              controller.selectChannel(sub.key);
                              Navigator.pop(sheetContext);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      key: const ValueKey('channel-open-manage'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('管理频道'),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        unawaited(_openManage());
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            PageHeader(
              title: '频道',
              actions: [
                IconButton(
                  key: const ValueKey('channel-all-channels'),
                  tooltip: '全部频道',
                  onPressed: controller == null ? null : _openAllChannels,
                  icon: const Icon(Icons.public_rounded),
                ),
                IconButton(
                  key: const ValueKey('channel-manage-button'),
                  tooltip: '频道与屏蔽规则',
                  onPressed: controller == null ? null : _openManage,
                  icon: const Icon(Icons.tune_rounded),
                ),
                IconButton(
                  key: const ValueKey('channel-refresh'),
                  tooltip: '刷新',
                  onPressed: controller == null || controller.isRefreshing
                      ? null
                      : _refresh,
                  icon: controller?.isRefreshing == true
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loadingStore) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_bootstrapError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 44),
              const SizedBox(height: 12),
              Text('频道数据打开失败\n$_bootstrapError', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _bootstrap, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    if (controller.subscriptions.isEmpty) return _emptyState(context, controller);
    return _feed(context, controller);
  }

  Widget _emptyState(BuildContext context, ChannelController controller) {
    final p = HgPalette.of(context);
    return ListView(
      key: const ValueKey('channel-empty-state'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 38, 24, 130),
      children: [
        Center(
          child: Icon(Icons.campaign_outlined, size: 68, color: p.on),
        ),
        const SizedBox(height: 18),
        Text(
          '还没有订阅频道',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: p.on,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '输入公开频道用户名或链接，例如 telegram、t.me/durov',
          textAlign: TextAlign.center,
          style: TextStyle(color: p.on, fontSize: 14, height: 1.5),
        ),
        const SizedBox(height: 22),
        TextField(
          key: const ValueKey('channel-username-input'),
          controller: _input,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => unawaited(_subscribe()),
          decoration: channelFieldDecoration(
            context,
            hint: '频道用户名 / 链接',
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: SizedBox(
            width: 150,
            child: FilledButton(
              key: const ValueKey('channel-subscribe'),
              style: channelPrimaryButtonStyle(),
              onPressed: _subscribing ? null : _subscribe,
              child: _subscribing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('订阅'),
            ),
          ),
        ),
        if (_subscribeError != null) ...[
          const SizedBox(height: 14),
          Text(
            _subscribeError!,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13),
          ),
        ],
        const SizedBox(height: 18),
        if (controller.tdlib.hasCredentials)
          Center(
            child: TextButton.icon(
              onPressed: () => unawaited(controller.tdlib.start()),
              icon: const Icon(Icons.login_rounded, size: 18),
              label: Text(
                controller.tdlib.isLoggedIn
                    ? 'TDLib 已登录，可切换完整频道内容'
                    : '已保存 TDLib 凭据，启动登录',
              ),
            ),
          ),
      ],
    );
  }

  Widget _feed(BuildContext context, ChannelController controller) {
    final p = HgPalette.of(context);
    final all = controller.entries();
    final visible = all.where((e) => !e.blocked).toList();
    final blocked = all.where((e) => e.blocked).toList();
    final hideMode = controller.store.prefs.hideMode;
    final showBlocked = hideMode == ChannelHideMode.collapse && _showBlocked;
    final anyLoading = controller.subscriptions.any(
      (s) => controller.isLoading(s.key) && controller.feedFor(s.key) == null,
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        key: const ValueKey('channel-feed-list'),
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          120 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  '${visible.length} 条 · 已屏蔽 ${blocked.length}',
                  key: const ValueKey('channel-counts'),
                  style: TextStyle(color: p.mut, fontSize: 13),
                ),
                Text('·', style: TextStyle(color: p.dim)),
                GestureDetector(
                  onTap: _openAllChannels,
                  child: Text(
                    controller.selectedKey == null
                        ? '全部频道'
                        : (controller.subscriptions
                                  .where((s) => s.key == controller.selectedKey)
                                  .firstOrNull
                                  ?.displayName ??
                              '全部频道'),
                    style: TextStyle(
                      color: p.on,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (controller.selectedKey != null)
                  GestureDetector(
                    onTap: () => controller.selectChannel(null),
                    child: Text('查看全部', style: TextStyle(color: p.mut, fontSize: 12)),
                  ),
              ],
            ),
          ),
          for (final entry in controller.errors.entries)
            _ErrorBanner(
              key: ValueKey('channel-error-${entry.key}'),
              message: entry.value,
              onRetry: () => unawaited(controller.refreshOne(entry.key)),
            ),
          if (controller.subscriptions.any(
            (s) => controller.feedFor(s.key)?.nextBefore != null,
          ))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '公开预览只显示网页能看到的最近帖子；需要完整历史请使用 TDLib 登录。',
                style: TextStyle(color: p.dim, fontSize: 12),
              ),
            ),
          if (anyLoading && all.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (!anyLoading && all.isEmpty && controller.errors.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Column(
                children: [
                  Icon(Icons.inbox_outlined, size: 46, color: p.dim),
                  const SizedBox(height: 10),
                  Text(
                    controller.hasAnyPosts ? '当前筛选没有帖子' : '还没有内容',
                    style: TextStyle(color: p.mut, fontSize: 15),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '点右上角刷新，或在频道管理里检查订阅',
                    style: TextStyle(color: p.dim, fontSize: 12),
                  ),
                ],
              ),
            ),
          for (final entry in visible)
            ChannelPostCard(
              key: ValueKey('channel-post-${entry.post.channelUsername}-${entry.post.messageId}'),
              entry: entry,
              controller: controller,
              restricted: controller.store.subscriptions
                  .where((s) => s.username == entry.post.channelUsername)
                  .any((s) => s.restricted),
              onPlay: _playPostVideo,
              onOpenUrl: _openUrl,
            ),
          if (showBlocked)
            for (final entry in blocked)
              Opacity(
                opacity: .62,
                child: ChannelPostCard(
                  key: ValueKey('channel-blocked-${entry.post.channelUsername}-${entry.post.messageId}'),
                  entry: entry,
                  controller: controller,
                  restricted: controller.store.subscriptions
                      .where((s) => s.username == entry.post.channelUsername)
                      .any((s) => s.restricted),
                  onPlay: _playPostVideo,
                  onOpenUrl: _openUrl,
                ),
              ),
          if (blocked.isNotEmpty && hideMode == ChannelHideMode.collapse)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Center(
                child: TextButton.icon(
                  key: const ValueKey('channel-toggle-blocked'),
                  onPressed: () => setState(() => _showBlocked = !_showBlocked),
                  icon: Icon(_showBlocked ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                  label: Text(
                    _showBlocked
                        ? '收起已屏蔽 $blocked.length 条'
                        : '折叠为「已屏蔽」$blocked.length 条 · 点击查看',
                  ),
                ),
              ),
            ),
          if (blocked.isNotEmpty && hideMode == ChannelHideMode.hide)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Center(
                child: Text(
                  '已按屏蔽方式直接隐藏 ${blocked.length} 条',
                  style: TextStyle(color: p.dim, fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _postTitle(ChannelPost post) {
    for (final line in post.text.split('\n')) {
      final value = line.trim();
      if (value.isNotEmpty) {
        return value.length > 36 ? '${value.substring(0, 36)}…' : value;
      }
    }
    return post.displayChannel;
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return;
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('无法打开这个链接')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('无法打开这个链接')),
        );
      }
    }
  }

  Future<void> _playPostVideo(ChannelPost post, ChannelVideo video) async {
    final controller = _controller;
    if (controller == null) return;
    if (video.isTdlib) {
      final path = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ChannelTdlibDownloadDialog(
          tdlib: controller.tdlib,
          video: video,
        ),
      );
      if (!mounted || path == null) return;
      await _openPlayback(
        ChannelMediaRequest(
          id: 'tdlib:${post.channelUsername}/'
              '${post.messageId}:${video.fileId}',
          title: _postTitle(post),
          url: path,
          channelName: post.displayChannel,
          channelUsername: post.channelUsername,
          local: true,
          messageId: post.messageId,
        ),
      );
      return;
    }
    if (video.hasDirectUrl) {
      await _openPlayback(
        ChannelMediaRequest(
          id: 'telegram:${post.channelUsername}/${post.messageId}',
          title: _postTitle(post),
          url: video.url,
          channelName: post.displayChannel,
          channelUsername: post.channelUsername,
          cover: video.thumbnail,
          headers: const {'Referer': 'https://t.me/'},
          messageId: post.messageId,
        ),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('未登录只能看公开预览：这个视频没有公开直链，请完成 TDLib 登录，或在 Telegram 中打开原帖。'),
        duration: Duration(seconds: 4),
      ),
    );
  }

  Future<void> _openPlayback(ChannelMediaRequest request) async {
    final repository = AppScope.of(context).repository;
    final handle = ChannelPlaybackAdapter.buildHandle(
      repository: repository,
      store: widget.store,
      request: request,
    );
    try {
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => PlaybackPage(store: widget.store, handle: handle),
        ),
      );
    } catch (_) {
      handle.dispose();
      rethrow;
    }
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: scheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer, fontSize: 13, height: 1.4),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class ChannelPostCard extends StatelessWidget {
  const ChannelPostCard({
    super.key,
    required this.entry,
    required this.controller,
    required this.restricted,
    required this.onPlay,
    required this.onOpenUrl,
  });

  final ChannelEntry entry;
  final ChannelController controller;
  final bool restricted;
  final void Function(ChannelPost post, ChannelVideo video) onPlay;
  final void Function(String url) onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final post = entry.post;
    final p = HgPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final postUrl = post.channelUsername.isNotEmpty && post.messageId > 0
        ? 'https://t.me/${post.channelUsername}/${post.messageId}'
        : '';
    final title = post.displayChannel;
    final initial = title.replaceFirst('@', '').trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: entry.blocked ? p.s2 : p.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: entry.blocked ? scheme.outlineVariant : p.edge,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entry.blocked && entry.reasons.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.errorContainer.withValues(alpha: .55),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '已屏蔽：${entry.reasons.join('；')}',
                style: TextStyle(color: scheme.onErrorContainer, fontSize: 12),
              ),
            ),
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: channelActionColor.withValues(alpha: .14),
                foregroundColor: p.on,
                child: Text(
                  initial.isEmpty ? '频' : initial.characters.first,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.on,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (restricted) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: scheme.errorContainer.withValues(alpha: .7),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '限制级',
                              style: TextStyle(color: scheme.onErrorContainer, fontSize: 10),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (post.channelUsername.isNotEmpty) '@${post.channelUsername}',
                        if (post.date != null) _formatChannelDate(post.date!),
                      ].join(' · '),
                      style: TextStyle(color: p.dim, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (post.fromTdlib)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text('TDLib', style: TextStyle(color: p.dim, fontSize: 11)),
                ),
            ],
          ),
          if (post.text.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              post.text.trim(),
              style: TextStyle(color: p.on, fontSize: 14.5, height: 1.5),
            ),
          ],
          if (post.photos.isNotEmpty || post.photoFileIds.isNotEmpty) ...[
            const SizedBox(height: 10),
            _ChannelPhotos(post: post, tdlib: controller.tdlib),
          ],
          if (post.videos.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final video in post.videos)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ChannelVideoTile(
                  video: video,
                  tdlib: controller.tdlib,
                  onTap: () => onPlay(post, video),
                ),
              ),
          ],
          if (post.buttons.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final button in post.buttons)
                  OutlinedButton(
                    onPressed: () => onOpenUrl(button.url),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: const Size(0, 36),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      button.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              if (post.views > 0) ...[
                Icon(Icons.visibility_outlined, size: 15, color: p.dim),
                const SizedBox(width: 4),
                Text(
                  _formatChannelViews(post.views),
                  style: TextStyle(color: p.dim, fontSize: 12),
                ),
              ],
              const Spacer(),
              if (postUrl.isNotEmpty)
                TextButton.icon(
                  onPressed: () => onOpenUrl(postUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: Text(
                    post.fromTdlib ? '在 Telegram 打开' : '打开原帖',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

String _formatChannelDate(DateTime date) {
  final local = date.toLocal();
  final now = DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');
  final time = '${two(local.hour)}:${two(local.minute)}';
  if (local.year == now.year) {
    return '${two(local.month)}-${two(local.day)} $time';
  }
  return '${local.year}-${two(local.month)}-${two(local.day)} $time';
}

String _formatChannelViews(int value) {
  if (value >= 100000000) {
    return '${(value / 100000000).toStringAsFixed(value >= 1000000000 ? 0 : 1)}亿';
  }
  if (value >= 10000) {
    return '${(value / 10000).toStringAsFixed(value >= 100000 ? 0 : 1)}万';
  }
  return '$value';
}

class _ChannelPhotos extends StatelessWidget {
  const _ChannelPhotos({required this.post, required this.tdlib});
  final ChannelPost post;
  final ChannelTdlibService tdlib;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (final url in post.photos.take(4)) {
      items.add(
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ChannelRemoteImage(url: url),
        ),
      );
    }
    for (final id in post.photoFileIds.take(4)) {
      items.add(_TdlibFileImage(tdlib: tdlib, fileId: id));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    if (items.length == 1) {
      return AspectRatio(aspectRatio: 16 / 10, child: items.first);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 6) / 2;
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final item in items)
              SizedBox(width: width, height: width * .74, child: item),
          ],
        );
      },
    );
  }
}

class _TdlibFileImage extends StatelessWidget {
  const _TdlibFileImage({required this.tdlib, required this.fileId});
  final ChannelTdlibService tdlib;
  final int fileId;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: tdlib.localFile(fileId),
      builder: (context, snapshot) {
        final path = snapshot.data;
        if (path != null) {
          return Image.file(
            File(path),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const _TdlibMediaPlaceholder(
              icon: Icons.image_outlined,
            ),
          );
        }
        if (snapshot.hasError) {
          return const _TdlibMediaPlaceholder(icon: Icons.broken_image_outlined);
        }
        if (snapshot.connectionState == ConnectionState.done) {
          // localFile 返回 null：下载失败或文件不可用，不再无限转圈。
          return const _TdlibMediaPlaceholder(icon: Icons.broken_image_outlined);
        }
        return const _TdlibMediaPlaceholder(
          icon: Icons.image_outlined,
          loading: true,
        );
      },
    );
  }
}

/// 频道公开预览图片（走 channelFindProxy）。
class ChannelRemoteImage extends StatelessWidget {
  const ChannelRemoteImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.placeholder,
  });
  final String url;
  final BoxFit fit;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: ChannelRemoteImageLoader.load(url),
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data != null) {
          return Image.memory(
            data,
            fit: fit,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                placeholder ??
                const _TdlibMediaPlaceholder(icon: Icons.broken_image_outlined),
          );
        }
        if (snapshot.connectionState == ConnectionState.done) {
          return placeholder ??
              const _TdlibMediaPlaceholder(icon: Icons.broken_image_outlined);
        }
        return placeholder ??
            const _TdlibMediaPlaceholder(
              icon: Icons.image_outlined,
              loading: true,
            );
      },
    );
  }
}

class _TdlibMediaPlaceholder extends StatelessWidget {
  const _TdlibMediaPlaceholder({required this.icon, this.loading = false});
  final IconData icon;
  final bool loading;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        colors: [Color(0xFF283142), Color(0xFF151A24)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: Center(
      child: loading
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
            )
          : Icon(icon, color: Colors.white54),
    ),
  );
}

class _ChannelVideoTile extends StatelessWidget {
  const _ChannelVideoTile({
    required this.video,
    required this.tdlib,
    required this.onTap,
  });

  final ChannelVideo video;
  final ChannelTdlibService tdlib;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final playable = video.hasSource;
    Widget thumb = video.thumbnail.isNotEmpty
        ? ChannelRemoteImage(
            url: video.thumbnail,
            placeholder: const _TdlibMediaPlaceholder(
              icon: Icons.play_circle_outline_rounded,
            ),
          )
        : video.thumbnailFileId != null
        ? _TdlibFileImage(tdlib: tdlib, fileId: video.thumbnailFileId!)
        : const _TdlibMediaPlaceholder(icon: Icons.play_circle_outline_rounded);
    if (video.hasSource && video.thumbnail.isEmpty && video.thumbnailFileId == null) {
      thumb = const _TdlibMediaPlaceholder(icon: Icons.play_circle_outline_rounded);
    }
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('channel-video-${video.fileId ?? video.url.hashCode}'),
        onTap: onTap,
        child: AspectRatio(
          aspectRatio: video.width > 0 && video.height > 0
              ? (video.width / video.height).clamp(0.6, 2.2)
              : 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              thumb,
              const ColoredBox(color: Color(0x33000000)),
              Center(
                child: Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .46),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: .65)),
                  ),
                  child: Icon(
                    playable ? Icons.play_arrow_rounded : Icons.lock_outline_rounded,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
              ),
              if (video.durationSeconds > 0)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .62),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _formatDuration(video.durationSeconds),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
              if (video.needsLogin && video.isTdlib == false)
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 8,
                  child: Text(
                    '网页预览不提供直链 · 需 TDLib 登录',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: .9),
                      fontSize: 12,
                      shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
                    ),
                  ),
                ),
              if (video.isTdlib)
                Positioned(
                  left: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .58),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'TDLib · 点击下载后播放',
                      style: TextStyle(color: Colors.white, fontSize: 11),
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

String _formatDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// TDLib 视频下载进度对话框：完成后返回本机文件路径；取消/关闭返回 null。
class ChannelTdlibDownloadDialog extends StatefulWidget {
  const ChannelTdlibDownloadDialog({
    super.key,
    required this.tdlib,
    required this.video,
  });
  final ChannelTdlibService tdlib;
  final ChannelVideo video;

  @override
  State<ChannelTdlibDownloadDialog> createState() =>
      _ChannelTdlibDownloadDialogState();
}

class _ChannelTdlibDownloadDialogState extends State<ChannelTdlibDownloadDialog> {
  final _progress = ValueNotifier<ChannelDownloadProgress>(
    const ChannelDownloadProgress(),
  );
  String? _error;
  bool _cancelling = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;
    final fileId = widget.video.fileId;
    if (fileId == null) {
      setState(() => _error = '视频文件 id 无效');
      return;
    }
    try {
      final path = await widget.tdlib.downloadVideo(
        fileId,
        progress: _progress,
        expectedSize: widget.video.size,
      );
      if (mounted) Navigator.of(context).pop(path);
    } on ChannelDownloadCancelled {
      if (mounted) Navigator.of(context).pop();
    } on ChannelException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '视频下载失败，请重试');
    }
  }

  void _cancel() {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    final fileId = widget.video.fileId;
    if (fileId != null) widget.tdlib.cancelDownload(fileId);
    Navigator.of(context).pop();
  }

  // 不主动 dispose _progress：取消下载后 TDLib 可能还会发一条 updateFile，
  // 让进度通知器随对象一起被 GC，避免在已释放的 ValueNotifier 上 setState。

  String _sizeLabel(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('下载频道视频'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null)
            Text(_error!, style: TextStyle(color: scheme.error))
          else
            ValueListenableBuilder<ChannelDownloadProgress>(
              valueListenable: _progress,
              builder: (context, value, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: value.fraction > 0 ? value.fraction : null,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    value.total > 0
                        ? '${_sizeLabel(value.downloaded)} / ${_sizeLabel(value.total)}'
                        : '正在从 Telegram 下载…',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '下载到本机 TDLib 缓存后，用小果现有播放器播放',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _cancel,
          child: Text(_error == null ? '取消下载' : '关闭'),
        ),
        if (_error != null)
          FilledButton(
            onPressed: () {
              setState(() {
                _error = null;
                _started = false;
                _cancelling = false;
              });
              unawaited(_start());
            },
            child: const Text('重试'),
          ),
      ],
    );
  }
}
