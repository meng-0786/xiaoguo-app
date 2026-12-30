import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../source_health.dart';

/// 一键检测 / 站源测速：打开后真实探测传入的站源，每批完成后回调最新结果。
/// 完成后成功项按延迟升序排列，失败项殿后；显示已检测 x/y、通过 / 未通过数量、
/// 失败原因；失败的可以重试，也可以「清理未通过」（二次确认，只移除未通过的）。
Future<void> showSourceSpeedRanking(
  BuildContext context, {
  required List<SourceSite> sources,
  required AppRepository repository,
  LocalStore? store,
  Map<String, SourceCheckResult> initial = const {},
  ValueChanged<Map<String, SourceCheckResult>>? onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _SourceSpeedRanking(
    sources: sources,
    repository: repository,
    store: store,
    initial: initial,
    onChanged: onChanged,
  ),
);

class _SourceSpeedRanking extends StatefulWidget {
  const _SourceSpeedRanking({
    required this.sources,
    required this.repository,
    this.store,
    required this.initial,
    this.onChanged,
  });
  final List<SourceSite> sources;
  final AppRepository repository;
  final LocalStore? store;
  final Map<String, SourceCheckResult> initial;
  final ValueChanged<Map<String, SourceCheckResult>>? onChanged;

  @override
  State<_SourceSpeedRanking> createState() => _SourceSpeedRankingState();
}

class _SourceSpeedRankingState extends State<_SourceSpeedRanking> {
  late final Map<String, SourceCheckResult> _checks = {...widget.initial};
  late final List<SourceSite> _sources = [...widget.sources];
  var _started = false;
  var _cleaning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;
    final pending = [
      for (final source in _sources)
        if (!_checks.containsKey(source.id)) source,
    ];
    await _probe(pending);
  }

  Future<void> _probe(List<SourceSite> pending) async {
    // 最多八路并发，每个源一返回就立刻上屏并排序；
    // 不再等同批最慢的那个，慢源不会拖住其它站的延迟显示。
    var next = 0;
    Future<void> worker() async {
      while (next < pending.length) {
        final source = pending[next++];
        final result = await probeSource(widget.repository, source);
        if (!mounted) return;
        setState(() => _checks[source.id] = result);
        widget.onChanged?.call(Map.unmodifiable(_checks));
      }
    }

    await Future.wait([
      for (var i = 0; i < pending.length && i < 8; i++) worker(),
    ]);
  }

  Future<void> _retryFailed() async {
    if (_cleaning) return;
    final failed = [
      for (final source in _sources)
        if (_checks[source.id]?.ok == false) source,
    ];
    if (failed.isEmpty) return;
    setState(() {
      for (final source in failed) {
        _checks.remove(source.id);
      }
    });
    widget.onChanged?.call(Map.unmodifiable(_checks));
    await _probe(failed);
  }

  Future<void> _cleanFailed() async {
    if (_cleaning) return;
    final failed = [
      for (final source in _sources)
        if (_checks[source.id]?.ok == false) source,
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
            key: const ValueKey('speed-clean-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('清理未通过')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() => _cleaning = true);
    final removed = <String>[];
    final keep = <String>[];
    for (final source in failed) {
      try {
        await widget.repository.uninstallModule(source.id);
        removed.add(source.id);
      } catch (_) {
        keep.add(source.id);
      }
    }
    try {
      await widget.store?.reload();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cleaning = false;
      _sources.removeWhere((source) => removed.contains(source.id));
      for (final id in removed) {
        _checks.remove(id);
      }
    });
    widget.onChanged?.call(Map.unmodifiable(_checks));
    if (keep.isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(tr('有 {0} 个未能清理，请稍后重试', [keep.length]))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final completed = rankSourceChecks(_checks);
    final names = {for (final source in _sources) source.id: source.name};
    final pending = [
      for (final source in _sources)
        if (!_checks.containsKey(source.id)) source,
    ];
    final total = completed.length + pending.length;
    final passed = completed.where((entry) => entry.value.ok).length;
    final failed = completed.length - passed;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('站源测速排行'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (pending.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  IconButton(
                    key: const ValueKey('speed-rank-close'),
                    tooltip: tr('关闭'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Text(
                tr('已检测 {0}/{1} · 通过 {2} · 未通过 {3}', [
                  completed.length,
                  total,
                  passed,
                  failed,
                ]),
                key: const ValueKey('speed-summary'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 12),
                itemCount: total,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  indent: 24,
                  endIndent: 24,
                  color: colors.outlineVariant.withValues(alpha: 0.55),
                ),
                itemBuilder: (context, index) {
                  if (index < completed.length) {
                    final entry = completed[index];
                    return _SpeedRow(
                      id: entry.key,
                      name: names[entry.key] ?? entry.key,
                      result: entry.value,
                    );
                  }
                  final site = pending[index - completed.length];
                  return _SpeedRow(id: site.id, name: site.name, result: null);
                },
              ),
            ),
            if (failed > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('speed-retry-failed'),
                        onPressed: pending.isEmpty && !_cleaning
                            ? _retryFailed
                            : null,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(tr('重试未通过')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('speed-clean-failed'),
                        onPressed: pending.isEmpty && !_cleaning
                            ? _cleanFailed
                            : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.error,
                        ),
                        icon: _cleaning
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.cleaning_services_outlined,
                                size: 18,
                              ),
                        label: Text(tr('清理未通过 ({0})', [failed])),
                      ),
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

class _SpeedRow extends StatelessWidget {
  const _SpeedRow({required this.id, required this.name, this.result});
  final String id;
  final String name;
  final SourceCheckResult? result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final check = result;
    final color = check == null
        ? colors.outline
        : check.ok
        ? (check.elapsed > 1000 ? Colors.orange : Colors.green)
        : colors.error;
    return Padding(
      key: ValueKey('speed-row-$id'),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  key: ValueKey('speed-name-$id'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              if (check == null)
                SizedBox.square(
                  dimension: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.outlineVariant,
                    ),
                  ),
                )
              else ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  check.ok ? '${check.elapsed} ms' : tr('未通过'),
                  key: ValueKey('speed-latency-$id'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: check.ok ? colors.onSurfaceVariant : colors.error,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          if (check != null && !check.ok && check.error.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                tr('失败原因：{0}', [check.error.trim()]),
                key: ValueKey('speed-error-$id'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ),
        ],
      ),
    );
  }
}
